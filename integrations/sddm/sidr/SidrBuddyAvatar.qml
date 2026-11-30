import QtQuick

// Self-contained QtQuick Canvas port of Sidr's Coucou Mochi physics & 3D squircle avatar
// for SDDM (zero Quickshell / KDE dependencies). Features boot pop-out + wave + happy greet.
Item {
    id: buddy

    property string stateName: "idle" // "idle"|"greet"|"done"|"error"|"dizzy"
    property color accentColor: "#88c0d0"
    property bool reducedMotion: false
    property real buddySize: 124

    // Cursor tracking vector (-1 .. 1)
    property real lookX: 0.0
    property real lookY: 0.0
    property bool pointerActive: false

    // Pop-out spring container properties
    property real popScale: 0.35
    property real popOffsetY: 34.0
    property real popOpacity: 0.0

    readonly property string effectiveState: buddy._dizzyActive ? "dizzy" : buddy.stateName

    // Internal BotEngine physics state
    property real _yaw: 0.0
    property real _pitch: 0.0
    property real _roll: 0.0
    property real _tilt: 0.0
    property real _open: 1.0
    property real _sx: 1.0
    property real _sy: 1.0
    property real _ox: 0.0
    property real _oy: 0.0
    property real _es: 1.0
    property real _tint: 0.0
    property real _hands: 0.0
    property real _blush: 0.0

    property var _col: [0.533, 0.753, 0.816]
    property var _colT: [0.533, 0.753, 0.816]
    property real _tintT: 0.0
    property real _tgTilt: 0.0

    property string _eyeOverride: ""
    property real _eyeOverrideUntil: 0.0

    property var _tweens: ({})
    property var _locks: ({})
    property var _particles: []
    property var _slapTimes: []
    property real _rubLastX: 0.0
    property int _rubDir: 0
    property var _rubFlips: []
    property real _petCooldownUntil: 0.0
    property real _idleGlanceX: 0.0
    property real _idleGlanceY: 0.0
    property real _idleGlanceUntil: 0.0
    property bool _dizzyActive: false
    property real _waveStart: 0.0
    property real _waveUntil: 0.0
    property real _t0: Date.now() / 1000.0
    property real _lastTick: 0.0
    property bool _engineActive: false

    implicitWidth: buddy.buddySize
    implicitHeight: buddy.buddySize

    transform: Translate { y: buddy.popOffsetY }
    scale: buddy.popScale
    opacity: buddy.popOpacity

    function _nowSec() {
        return Date.now() / 1000.0;
    }

    function _ease(name, t) {
        if (name === "out") return 1 - Math.pow(1 - t, 3);
        if (name === "inOut") return t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2;
        if (name === "back") {
            const c1 = 1.7;
            const c3 = c1 + 1;
            return 1 + c3 * Math.pow(t - 1, 3) + c1 * Math.pow(t - 1, 2);
        }
        return t;
    }

    function _startAnim(prop, keys, onComplete) {
        const cur = buddy["_" + prop];
        const nextTw = Object.assign({}, buddy._tweens);
        nextTw[prop] = {
            keys: keys,
            idx: 0,
            from: cur !== undefined ? cur : 0,
            startMs: Date.now(),
            onComplete: onComplete || null
        };
        buddy._tweens = nextTw;
        const nextLk = Object.assign({}, buddy._locks);
        nextLk[prop] = true;
        buddy._locks = nextLk;
        buddy._wakeEngine();
    }

    function _wakeEngine() {
        if (buddy.reducedMotion) {
            buddyCanvas.requestPaint();
            return;
        }
        if (!buddy._engineActive) {
            buddy._lastTick = buddy._nowSec();
            buddy._engineActive = true;
        }
    }

    function _scheduleNextBlink() {
        blinkWakeTimer.interval = Math.round(2400 + Math.random() * 3200);
        blinkWakeTimer.restart();
    }

    function _emit(kind, count) {
        if (buddy.reducedMotion) return;
        const arr = buddy._particles.slice();
        for (let i = 0; i < count; i++) {
            arr.push({
                kind: kind,
                x: (Math.random() - 0.5) * 1.15,
                y: -0.78 - Math.random() * 0.25,
                vx: (Math.random() - 0.5) * 0.42,
                vy: -(0.48 + Math.random() * 0.36),
                age: -i * 0.11,
                life: 1.45 + Math.random() * 0.45,
                rot: Math.random() * Math.PI * 2,
                size: 0.15 + Math.random() * 0.08
            });
        }
        buddy._particles = arr;
        buddy._wakeEngine();
    }

    function blink() {
        if (buddy.reducedMotion || buddy._locks["open"]) return;
        buddy._startAnim("open", [
            { target: 0.06, duration: 70, ease: "inOut" },
            { target: 1.0,  duration: 130, ease: "out" }
        ]);
    }

    function squash() {
        if (buddy.reducedMotion) return;
        buddy._startAnim("sy", [
            { target: 0.76, duration: 75, ease: "out" },
            { target: 1.14, duration: 140, ease: "out" },
            { target: 1.0,  duration: 180, ease: "inOut" }
        ]);
        buddy._startAnim("sx", [
            { target: 1.20, duration: 75, ease: "out" },
            { target: 0.92, duration: 140, ease: "out" },
            { target: 1.0,  duration: 180, ease: "inOut" }
        ]);
    }

    function doRoll(durationMs, turns) {
        if (buddy.reducedMotion) return;
        const t = turns || 1;
        buddy._roll = 0;
        buddy._startAnim("roll", [
            { target: Math.PI * 2 * t, duration: durationMs || 900, ease: "inOut" }
        ], function() {
            buddy._roll = 0;
        });
    }

    function triggerPopOutAndGreet() {
        if (buddy.reducedMotion) {
            buddy.popScale = 1.0;
            buddy.popOffsetY = 0.0;
            buddy.popOpacity = 1.0;
            buddyCanvas.requestPaint();
            return;
        }
        buddy.popScale = 0.32;
        buddy.popOffsetY = 38.0;
        buddy.popOpacity = 0.0;
        popEntranceAnim.restart();
        popWaveDelayTimer.restart();
    }

    function triggerGreet() {
        if (buddy.reducedMotion) return;
        const now = buddy._nowSec();
        buddy.stateName = "greet";
        buddy._waveStart = now;
        buddy._waveUntil = now + 1.85;
        buddy._eyeOverride = "happy";
        buddy._eyeOverrideUntil = now + 1.55;
        buddy._emit("spark", 4);
        buddy._emit("heart", 2);
        buddy._startAnim("hands", [{ target: 1.0, duration: 140, ease: "out" }]);
        buddy._startAnim("oy", [
            { target: -0.32, duration: 140, ease: "out" },
            { target:  0.04, duration: 170, ease: "inOut" },
            { target: -0.24, duration: 130, ease: "out" },
            { target:  0.02, duration: 150, ease: "inOut" },
            { target: -0.14, duration: 110, ease: "out" },
            { target:  0.0,  duration: 210, ease: "back" }
        ]);
        buddy._startAnim("sy", [
            { target: 0.76, duration: 80,  ease: "out" },
            { target: 1.20, duration: 140, ease: "out" },
            { target: 0.84, duration: 160, ease: "inOut" },
            { target: 1.13, duration: 120, ease: "out" },
            { target: 0.90, duration: 150, ease: "inOut" },
            { target: 1.0,  duration: 220, ease: "back" }
        ]);
        buddy._startAnim("sx", [
            { target: 1.20, duration: 80,  ease: "out" },
            { target: 0.86, duration: 140, ease: "out" },
            { target: 1.12, duration: 160, ease: "inOut" },
            { target: 0.92, duration: 120, ease: "out" },
            { target: 1.06, duration: 150, ease: "inOut" },
            { target: 1.0,  duration: 220, ease: "back" }
        ]);
        buddy._startAnim("blush", [
            { target: 0.85, duration: 220, ease: "out" },
            { target: 0.75, duration: 1450, ease: "lin" },
            { target: 0.0,  duration: 450, ease: "inOut" }
        ]);
        greetRetractTimer.restart();
        buddy._wakeEngine();
    }

    function triggerUnlockSuccess() {
        buddy.stateName = "done";
        buddy._eyeOverride = "happy";
        buddy._eyeOverrideUntil = buddy._nowSec() + 2.0;
        buddy.doRoll(880, 1);
        buddy._emit("spark", 6);
        buddy._emit("heart", 3);
        buddy._wakeEngine();
    }

    function triggerErrorShake() {
        buddy.stateName = "error";
        const now = buddy._nowSec();
        buddy._eyeOverride = "flat";
        buddy._eyeOverrideUntil = now + 1.1;
        buddy._startAnim("ox", [
            { target:  0.14, duration: 55, ease: "out" },
            { target: -0.14, duration: 75, ease: "inOut" },
            { target:  0.10, duration: 70, ease: "inOut" },
            { target: -0.07, duration: 65, ease: "inOut" },
            { target:  0.0,  duration: 90, ease: "out" }
        ]);
        errorResetTimer.restart();
        buddy._wakeEngine();
    }

    function triggerPoke() {
        if (buddy.reducedMotion) return;
        const now = buddy._nowSec();
        if (buddy.effectiveState === "dizzy") return;
        const recent = buddy._slapTimes.filter(ts => (now - ts) < 1.7);
        recent.push(now);
        buddy._slapTimes = recent;
        buddy.squash();
        if (recent.length >= 3) {
            buddy._slapTimes = [];
            buddy._dizzyActive = true;
            buddy.doRoll(1200, 2);
            dizzyResetTimer.restart();
        } else {
            buddy._eyeOverride = "line";
            buddy._eyeOverrideUntil = now + 0.75;
            buddy._wakeEngine();
        }
    }

    function triggerPet() {
        if (buddy.reducedMotion) return;
        const now = buddy._nowSec();
        if (now < buddy._petCooldownUntil || buddy.effectiveState === "dizzy") return;
        buddy._petCooldownUntil = now + 1.5;
        buddy._eyeOverride = "heart";
        buddy._eyeOverrideUntil = now + 1.25;
        buddy._emit("heart", 4);
        buddy._emit("star", 2);
        buddy._startAnim("blush", [
            { target: 0.95, duration: 180, ease: "out" },
            { target: 0.85, duration: 950, ease: "lin" },
            { target: 0.0,  duration: 420, ease: "inOut" }
        ]);
        buddy._startAnim("oy", [
            { target: -0.16, duration: 120, ease: "out" },
            { target:  0.0,  duration: 240, ease: "back" }
        ]);
        buddy.squash();
        buddy._wakeEngine();
    }

    function handlePointerSweep(normX) {
        if (buddy.reducedMotion) return;
        const now = buddy._nowSec();
        if (now < buddy._petCooldownUntil) return;
        const dx = normX - buddy._rubLastX;
        if (Math.abs(dx) < 0.09) return;
        const dir = dx > 0 ? 1 : -1;
        if (buddy._rubDir !== 0 && dir !== buddy._rubDir) {
            const recent = buddy._rubFlips.filter(ts => (now - ts) < 1.35);
            recent.push(now);
            buddy._rubFlips = recent;
            if (recent.length >= 4) {
                buddy._rubFlips = [];
                buddy._rubDir = 0;
                buddy.triggerPet();
                return;
            }
        }
        buddy._rubDir = dir;
        buddy._rubLastX = normX;
    }

    function _stateConfig(st) {
        const ac = buddy.accentColor;
        const acArr = [ac.r, ac.g, ac.b];
        if (st === "greet") {
            return { col: [0.796, 0.651, 0.969], tint: 0.42, eye: "happy", breathes: true, tilt: -0.04 };
        }
        if (st === "done") {
            return { col: [0.204, 0.831, 0.600], tint: 0.45, eye: "happy", breathes: false, tilt: 0 };
        }
        if (st === "error") {
            return { col: [0.957, 0.314, 0.369], tint: 0.72, eye: "flat", breathes: false, tilt: 0 };
        }
        if (st === "dizzy") {
            return { col: [0.957, 0.447, 0.714], tint: 0.65, eye: "spiral", breathes: false, tilt: 0 };
        }
        return { col: acArr, tint: 0.14, eye: "pill", breathes: true, tilt: 0 };
    }

    onEffectiveStateChanged: {
        const cfg = buddy._stateConfig(buddy.effectiveState);
        buddy._colT = cfg.col.slice();
        buddy._tintT = cfg.tint;
        buddy._tgTilt = cfg.tilt;
        buddy._wakeEngine();
    }

    onLookXChanged: buddy._wakeEngine()
    onLookYChanged: buddy._wakeEngine()
    onPointerActiveChanged: buddy._wakeEngine()

    Component.onCompleted: {
        const cfg = buddy._stateConfig(buddy.effectiveState);
        buddy._col = cfg.col.slice();
        buddy._colT = cfg.col.slice();
        buddy._tint = cfg.tint;
        buddy._tintT = cfg.tint;
        buddy._scheduleNextBlink();
        buddyCanvas.requestPaint();
    }

    ParallelAnimation {
        id: popEntranceAnim
        NumberAnimation {
            target: buddy
            property: "popScale"
            from: 0.32
            to: 1.0
            duration: 560
            easing.type: Easing.OutBack
            easing.overshoot: 1.55
        }
        NumberAnimation {
            target: buddy
            property: "popOffsetY"
            from: 38.0
            to: 0.0
            duration: 520
            easing.type: Easing.OutBack
            easing.overshoot: 1.3
        }
        NumberAnimation {
            target: buddy
            property: "popOpacity"
            from: 0.0
            to: 1.0
            duration: 280
            easing.type: Easing.OutCubic
        }
    }

    Timer {
        id: popWaveDelayTimer
        interval: 210
        onTriggered: buddy.triggerGreet()
    }

    Timer {
        id: greetRetractTimer
        interval: 1850
        onTriggered: {
            buddy._waveUntil = 0;
            buddy._startAnim("hands", [{ target: 0.0, duration: 220, ease: "inOut" }]);
            buddy.stateName = "idle";
            buddy._wakeEngine();
        }
    }

    Timer {
        id: errorResetTimer
        interval: 1200
        onTriggered: {
            if (buddy.stateName === "error") {
                buddy.stateName = "idle";
                buddy._wakeEngine();
            }
        }
    }

    Timer {
        id: dizzyResetTimer
        interval: 2000
        onTriggered: {
            buddy._dizzyActive = false;
            buddy.squash();
            buddy._wakeEngine();
        }
    }

    Timer {
        id: blinkWakeTimer
        running: false
        onTriggered: {
            if (buddy.visible && !buddy.reducedMotion && buddy.effectiveState !== "dizzy") {
                buddy.blink();
                if (Math.random() < 0.22) doubleBlinkTimer.restart();
                if (buddy.effectiveState === "idle" && !buddy.pointerActive && Math.random() < 0.42) {
                    buddy._idleGlanceX = (Math.random() - 0.5) * 0.90;
                    buddy._idleGlanceY = (Math.random() - 0.3) * 0.35;
                    buddy._idleGlanceUntil = buddy._nowSec() + 0.95;
                    buddy._wakeEngine();
                }
            }
            buddy._scheduleNextBlink();
        }
    }

    Timer {
        id: doubleBlinkTimer
        interval: 230
        onTriggered: buddy.blink()
    }

    Timer {
        id: frameTimer
        interval: 16
        repeat: true
        running: buddy.visible && !buddy.reducedMotion && buddy._engineActive
        onTriggered: {
            const now = buddy._nowSec();
            const dt = Math.min(0.06, Math.max(0.008, now - buddy._lastTick));
            buddy._lastTick = now;

            const st = buddy.effectiveState;
            const cfg = buddy._stateConfig(st);
            const t = now - buddy._t0;

            const twMap = buddy._tweens;
            const lkMap = buddy._locks;
            const twKeys = Object.keys(twMap);
            const nowMs = Date.now();
            for (let i = 0; i < twKeys.length; i++) {
                const prop = twKeys[i];
                const tw = twMap[prop];
                const k = tw.keys[tw.idx];
                const elapsed = nowMs - tw.startMs;
                const p = Math.min(1.0, Math.max(0.0, elapsed / Math.max(1, k.duration)));
                buddy["_" + prop] = tw.from + (k.target - tw.from) * buddy._ease(k.ease, p);
                if (p >= 1.0) {
                    tw.from = k.target;
                    tw.idx += 1;
                    tw.startMs = nowMs;
                    if (tw.idx >= tw.keys.length) {
                        const doneCb = tw.onComplete;
                        delete twMap[prop];
                        delete lkMap[prop];
                        if (doneCb) doneCb();
                    }
                }
            }

            if (buddy._eyeOverride !== "" && now > buddy._eyeOverrideUntil) {
                buddy._eyeOverride = "";
            }

            let ty = buddy.lookX * 0.62;
            let tp = buddy.lookY * 0.48;
            if (!buddy.pointerActive && st === "idle" && now < buddy._idleGlanceUntil) {
                ty = buddy._idleGlanceX * 0.55;
                tp = buddy._idleGlanceY * 0.40;
            }
            if (st === "dizzy") ty = Math.sin(t * 9.0) * 0.25;

            let tgTilt = cfg.tilt;
            if (now >= buddy._waveStart && now < buddy._waveUntil) {
                const wt = now - buddy._waveStart;
                tgTilt = -0.06 + Math.sin(2 * Math.PI * 1.2 * wt) * 0.08;
            }

            let tgSy = 1.0;
            let tgSx = 1.0;
            if (cfg.breathes) {
                tgSy = 1.0 + Math.sin(t * 1.8) * 0.032;
                tgSx = 1.0 - Math.sin(t * 1.8) * 0.018;
            }

            const kLook = 1 - Math.pow(0.0025, dt);
            const kGen  = 1 - Math.pow(0.0008, dt);
            if (!lkMap["yaw"])   buddy._yaw   += (ty - buddy._yaw) * kLook;
            if (!lkMap["pitch"]) buddy._pitch += (tp - buddy._pitch) * kLook;
            if (!lkMap["tilt"])  buddy._tilt  += (tgTilt - buddy._tilt) * kGen;
            if (!lkMap["sy"])    buddy._sy    += (tgSy - buddy._sy) * kGen;
            if (!lkMap["sx"])    buddy._sx    += (tgSx - buddy._sx) * kGen;
            buddy._tint += (buddy._tintT - buddy._tint) * kGen;

            const kCol = 1 - Math.pow(0.002, dt);
            buddy._col = [
                buddy._col[0] + (buddy._colT[0] - buddy._col[0]) * kCol,
                buddy._col[1] + (buddy._colT[1] - buddy._col[1]) * kCol,
                buddy._col[2] + (buddy._colT[2] - buddy._col[2]) * kCol
            ];

            if (buddy._particles.length > 0) {
                const kept = [];
                for (let pi = 0; pi < buddy._particles.length; pi++) {
                    const pt = buddy._particles[pi];
                    pt.age += dt;
                    if (pt.age < pt.life) kept.push(pt);
                }
                buddy._particles = kept;
            }

            buddyCanvas.requestPaint();
        }
    }

    Canvas {
        id: buddyCanvas
        anchors.fill: parent
        renderStrategy: Canvas.Cooperative

        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()

        function buildMochiPath(ctx, rx, ry) {
            const n = 72;
            const expN = 2.0 / 2.7;
            ctx.beginPath();
            for (let i = 0; i <= n; i++) {
                const a = (i / n) * Math.PI * 2;
                const ca = Math.cos(a);
                const sa = Math.sin(a);
                const px = rx * (ca >= 0 ? Math.pow(ca, expN) : -Math.pow(-ca, expN));
                const py = ry * (sa >= 0 ? Math.pow(sa, expN) : -Math.pow(-sa, expN));
                if (i === 0) ctx.moveTo(px, py);
                else ctx.lineTo(px, py);
            }
            ctx.closePath();
        }

        function drawHeart(ctx, sz) {
            ctx.beginPath();
            ctx.moveTo(0, sz * 0.38);
            ctx.bezierCurveTo(-sz * 1.05, -sz * 0.15, -sz * 0.5, -sz * 0.95, 0, -sz * 0.38);
            ctx.bezierCurveTo(sz * 0.5, -sz * 0.95, sz * 1.05, -sz * 0.15, 0, sz * 0.38);
            ctx.closePath();
        }

        function drawStar(ctx, outerR, innerR) {
            ctx.beginPath();
            for (let i = 0; i < 10; i++) {
                const r = (i % 2 === 0) ? outerR : innerR;
                const a = -Math.PI / 2 + i * (Math.PI / 5);
                const x = Math.cos(a) * r;
                const y = Math.sin(a) * r;
                if (i === 0) ctx.moveTo(x, y);
                else ctx.lineTo(x, y);
            }
            ctx.closePath();
        }

        function fillRoundedPill(ctx, x, y, w, h, r) {
            const cr = Math.min(w / 2, h / 2, r);
            ctx.beginPath();
            ctx.roundedRect(x, y, w, h, cr, cr);
            ctx.fill();
        }

        function drawEyeShape(ctx, shape, w, h, open, sd, now) {
            const ink = "#1A1412";
            ctx.fillStyle = ink;
            ctx.strokeStyle = ink;

            if (shape === "pill") {
                const hh = Math.max(h * open, w * 0.3);
                fillRoundedPill(ctx, -w / 2, -hh / 2, w, hh, Math.min(w / 2, hh / 2));
                return;
            }
            if (shape === "line") {
                ctx.save();
                ctx.rotate(-sd * 0.2);
                fillRoundedPill(ctx, -w * 0.78, -w * 0.21, w * 1.56, w * 0.42, w * 0.21);
                ctx.restore();
                return;
            }
            if (shape === "flat") {
                fillRoundedPill(ctx, -w * 0.72, -w * 0.2, w * 1.44, w * 0.4, w * 0.2);
                return;
            }
            if (shape === "happy") {
                ctx.beginPath();
                ctx.arc(0, h * 0.18, w * 0.82, Math.PI + 0.21, -0.21, false);
                ctx.lineWidth = Math.max(1.8, w * 0.52);
                ctx.lineCap = "round";
                ctx.stroke();
                return;
            }
            if (shape === "spiral") {
                ctx.beginPath();
                for (let a = 0; a < 4.4 * Math.PI; a += 0.25) {
                    const r = w * 0.06 + a * w * 0.058;
                    const aa = a + now * 9 * sd;
                    const px = Math.cos(aa) * r;
                    const py = Math.sin(aa) * r;
                    if (a === 0) ctx.moveTo(px, py);
                    else ctx.lineTo(px, py);
                }
                ctx.lineWidth = Math.max(1.4, w * 0.24);
                ctx.lineCap = "round";
                ctx.stroke();
                return;
            }
            if (shape === "heart") {
                drawHeart(ctx, w * 1.2);
                ctx.fillStyle = "#FF4D6D";
                ctx.fill();
                return;
            }
            const fhh = Math.max(h * open, w * 0.3);
            fillRoundedPill(ctx, -w / 2, -fhh / 2, w, fhh, Math.min(w / 2, fhh / 2));
        }

        onPaint: {
            const ctx = getContext("2d");
            const W = width;
            const H = height;
            ctx.clearRect(0, 0, W, H);
            if (W <= 4 || H <= 4) return;

            const R = Math.min(W, H) * 0.32;
            const rx = R * 1.14;
            const ry = R * 0.88;
            const cx = W / 2 + buddy._ox * R;
            const cy = H / 2 + buddy._oy * R + R * 0.08;
            const now = buddy._nowSec();

            // 1. Waving hands
            if (buddy._hands > 0.01 && R > 8) {
                const bodyH = 2 * ry;
                const hew = 0.30 * ry * buddy._hands;
                const heh = 0.26 * ry * buddy._hands;
                const hwB = rx * buddy._sx;
                const hhB = ry * buddy._sy;
                const isWaving = now >= buddy._waveStart && buddy._waveStart > 0 && now < buddy._waveUntil;

                for (let hi = -1; hi <= 1; hi += 2) {
                    let lx = hi * hwB * 1.06;
                    let ly = hhB * 0.68;
                    let hRot = 0;

                    if (hi > 0 && isWaving) {
                        const wt = now - buddy._waveStart;
                        const rise = Math.min(1.0, wt / 0.18);
                        const easeR = 1 - Math.pow(1 - rise, 3);
                        const wX = hwB * 1.08 + Math.cos(13 * wt) * 0.06 * bodyH;
                        const wY = -hhB * 0.22 - Math.sin(13 * wt) * 0.16 * bodyH;
                        lx = lx + (wX - lx) * easeR;
                        ly = ly + (wY - ly) * easeR;
                        hRot = (-0.5 + Math.sin(13 * wt) * 0.38) * easeR;
                    }

                    const cosT = Math.cos(buddy._tilt);
                    const sinT = Math.sin(buddy._tilt);
                    const wx = cx + cosT * lx - sinT * ly;
                    const wy = cy + sinT * lx + cosT * ly;

                    ctx.save();
                    ctx.translate(wx, wy);
                    if (hRot !== 0) ctx.rotate(hRot);
                    ctx.beginPath();
                    ctx.ellipse(-hew, -heh, hew * 2, heh * 2);
                    const hg = ctx.createLinearGradient(hew * 0.7, -heh * 0.85, -hew * 0.8, heh * 0.9);
                    hg.addColorStop(0, "#EDEDEF");
                    hg.addColorStop(1, "#C4C5CA");
                    ctx.fillStyle = hg;
                    ctx.fill();
                    ctx.strokeStyle = "rgba(0,0,0,0.14)";
                    ctx.lineWidth = 1;
                    ctx.stroke();
                    ctx.restore();
                }
            }

            // 2. Main 3D squircle body
            ctx.save();
            ctx.translate(cx, cy);
            if (buddy._tilt !== 0) ctx.rotate(buddy._tilt);
            ctx.scale(buddy._sx, buddy._sy);

            buildMochiPath(ctx, rx, ry);

            const bgGrad = ctx.createLinearGradient(rx * 0.7, -ry * 0.85, -rx * 0.8, ry * 0.9);
            bgGrad.addColorStop(0, "rgb(239, 240, 244)");
            bgGrad.addColorStop(1, "rgb(196, 197, 204)");
            ctx.fillStyle = bgGrad;
            ctx.fill();

            if (buddy._tint > 0.01) {
                const cr = Math.round(buddy._col[0] * 255);
                const cg = Math.round(buddy._col[1] * 255);
                const cb = Math.round(buddy._col[2] * 255);
                const tGrad = ctx.createLinearGradient(0, ry, 0, -ry);
                tGrad.addColorStop(0, "rgba(" + cr + "," + cg + "," + cb + "," + (0.72 * buddy._tint).toFixed(3) + ")");
                tGrad.addColorStop(1, "rgba(" + cr + "," + cg + "," + cb + ",0)");
                ctx.fillStyle = tGrad;
                ctx.fill();
            }

            const rimGrad = ctx.createRadialGradient(0, 0, R * 0.15, 0, 0, R * 1.25);
            rimGrad.addColorStop(0, "rgba(0,0,0,0)");
            rimGrad.addColorStop(0.6, "rgba(0,0,0,0)");
            rimGrad.addColorStop(1, "rgba(0,0,0,0.22)");
            ctx.fillStyle = rimGrad;
            ctx.fill();

            const hlGrad = ctx.createRadialGradient(rx * 0.34, -ry * 0.46, 0, rx * 0.34, -ry * 0.46, R * 0.44);
            hlGrad.addColorStop(0, "rgba(255,255,255,0.62)");
            hlGrad.addColorStop(1, "rgba(255,255,255,0)");
            ctx.fillStyle = hlGrad;
            ctx.fill();

            ctx.save();
            ctx.clip();

            const blushVal = Math.max(buddy._blush, buddy._tint * 0.45);
            if (blushVal > 0.01) {
                const yawShift = Math.sin(buddy._yaw) * rx * 0.8;
                ctx.fillStyle = "rgba(255, 118, 150, " + (0.52 * blushVal).toFixed(3) + ")";
                for (let bsd = -1; bsd <= 1; bsd += 2) {
                    const bx = bsd * rx * 0.55 + yawShift;
                    const by = ry * 0.22;
                    ctx.beginPath();
                    ctx.ellipse(bx - R * 0.17, by - R * 0.10, R * 0.34, R * 0.20);
                    ctx.fill();
                }
            }

            const cfg = buddy._stateConfig(buddy.effectiveState);
            const eyeShape = buddy._eyeOverride !== "" ? buddy._eyeOverride : cfg.eye;
            let rawPitch = -0.10 + buddy._pitch + buddy._roll;
            rawPitch = ((((rawPitch + Math.PI) % (Math.PI * 2)) + (Math.PI * 2)) % (Math.PI * 2)) - Math.PI;
            const cp = Math.cos(rawPitch);

            for (let sd = -1; sd <= 1; sd += 2) {
                const eyeYaw = sd * 0.37 + buddy._yaw;
                if (Math.cos(eyeYaw) * cp <= 0.04) continue;

                const ex = Math.sin(eyeYaw) * cp * rx;
                const ey = -Math.sin(rawPitch) * ry;
                const fx = Math.max(0.18, Math.cos(eyeYaw));
                const fy = Math.max(0.18, cp);
                const ew = R * 0.25 * buddy._es;
                const eh = R * 0.27 * buddy._es;

                ctx.save();
                ctx.translate(ex, ey);
                ctx.scale(fx, fy);
                drawEyeShape(ctx, eyeShape, ew, eh, buddy._open, sd, now);
                ctx.restore();
            }

            ctx.restore();
            ctx.restore();

            // 3. Particles
            for (let pi = 0; pi < buddy._particles.length; pi++) {
                const pt = buddy._particles[pi];
                if (pt.age <= 0) continue;
                const k = pt.age / pt.life;
                const alpha = k < 0.2 ? k / 0.2 : Math.max(0, 1 - (k - 0.2) / 0.8);
                const px = cx + (pt.x + pt.vx * pt.age) * R * 1.25;
                const py = cy + (pt.y + pt.vy * pt.age) * R * 1.25;
                const sz = Math.max(2.4, R * pt.size * (1 + k * 0.4));

                ctx.save();
                ctx.translate(px, py);
                ctx.globalAlpha = Math.min(1, Math.max(0, alpha));

                if (pt.kind === "spark") {
                    ctx.rotate(pt.rot);
                    drawStar(ctx, sz * 0.9, sz * 0.22);
                    ctx.fillStyle = "#FFFFFF";
                    ctx.fill();
                } else if (pt.kind === "star") {
                    ctx.rotate(pt.rot + pt.age * 2);
                    drawStar(ctx, sz, sz * 0.45);
                    ctx.fillStyle = "#F7B32B";
                    ctx.fill();
                } else if (pt.kind === "heart") {
                    ctx.rotate(Math.sin(pt.age * 6) * 0.3);
                    drawHeart(ctx, sz);
                    ctx.fillStyle = "#FF4D6D";
                    ctx.fill();
                }

                ctx.restore();
            }
        }
    }

    MouseArea {
        id: avatarMouse
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onEntered: {
            buddy.pointerActive = true;
        }
        onExited: {
            buddy.pointerActive = false;
            buddy.lookX = 0;
            buddy.lookY = 0;
        }
        onPositionChanged: function(mouse) {
            const nx = Math.max(-1, Math.min(1, (mouse.x / Math.max(1, width) - 0.5) * 2.0));
            const ny = Math.max(-1, Math.min(1, (mouse.y / Math.max(1, height) - 0.5) * 2.0));
            buddy.lookX = nx;
            buddy.lookY = ny;
            buddy.handlePointerSweep(nx);
        }
        onClicked: buddy.triggerGreet()
    }
}
