pragma ComponentBehavior: Bound
import QtQuick
import "../../themes"

// Sidr's native QML Canvas 3D squircle Mochi avatar engine:
// superellipse body with pearl + state tint shading & specular highlight, rosy blush,
// spherical 3D eye projection & foreshortening (yaw/pitch/roll), rapid blinks,
// peeking hands, animated status badge, spark/heart/z/sweat particles,
// full 360/720 roll on done/dizzy, bounce/scan/breathe, and poke/greet emotes.
Item {
    id: buddy

    property string stateName: "idle" // "idle"|"thinking"|"tool"|"searching"|"approval"|"question"|"done"|"error"|"sleeping"|"dizzy"
    property string toolName: ""
    property string companionSize: "default" // "default" | "compact" | "cursor"
    property real mouthAmp: 0.0
    property bool reducedMotion: Tokens.reducedMotion
    property real buddySize: companionSize === "cursor" ? 30 : (companionSize === "compact" ? 50 : 38)
    property color accentColor: Tokens.accentMauve

    // Cursor look vector (-1 .. 1) and ambient state inputs
    property real lookX: 0.0
    property real lookY: 0.0
    property bool pointerActive: false
    property bool asleep: false
    property real busyLevel: 0.0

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
        if (buddy._dizzyActive && (buddy.stateName === "idle" || buddy.stateName === "done")) {
            return "dizzy";
        }
        if (buddy.asleep && buddy.stateName === "idle") {
            return "sleeping";
        }
        if (buddy.stateName === "tool" && buddy.normalizedToolBadge === "Search") {
            return "searching";
        }
        return buddy.stateName;
    }

    readonly property color stateTint: {
        const st = buddy.effectiveState;
        if (st === "approval") return Tokens.warning;
        if (st === "question") return Tokens.accent;
        if (st === "error") return Tokens.danger;
        if (st === "done") return Tokens.success;
        if (st === "dizzy") return Tokens.warning;
        if (st === "sleeping") return Tokens.textSecondary;
        if (st === "thinking") return Tokens.accentHover;
        if (st === "searching") return Tokens.accent;
        if (st === "tool") return Tokens.accent;
        return buddy.accentColor;
    }

    // Internal BotEngine physics state (not Qt QML-bound on every frame — driven imperatively inside tick())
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
    property real _badgeS: 0.0

    property var _col: [0.902, 0.914, 0.933]
    property var _colT: [0.902, 0.914, 0.933]
    property real _tintT: 0.0
    property real _tgTilt: 0.0

    property string _eyeOverride: ""
    property real _eyeOverrideUntil: 0.0
    property string _badgeKind: "" // "" | "dots" | "bang" | "question" | "dot"
    property var _badgeColor: [0.9, 0.9, 0.9]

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
    property real _lastAmbient: 0.0
    property real _nextBlinkAt: 0.0
    property bool _engineActive: false

    implicitWidth: buddy.buddySize
    implicitHeight: buddy.buddySize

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
            buddy._applyStaticState();
            buddyCanvas.requestPaint();
            return;
        }
        if (!buddy._engineActive) {
            buddy._lastTick = buddy._nowSec();
            buddy._engineActive = true;
        }
    }

    function _scheduleNextBlink() {
        blinkWakeTimer.interval = Math.round(2200 + Math.random() * 3200);
        blinkWakeTimer.restart();
    }

    function _emit(kind, count) {
        if (buddy.reducedMotion) return;
        const arr = buddy._particles.slice();
        for (let i = 0; i < count; i++) {
            const isZ = kind === "z";
            arr.push({
                kind: kind,
                x: (Math.random() - 0.5) * 0.9 + (isZ ? 0.55 : 0),
                y: -0.72 - Math.random() * 0.2,
                vx: (Math.random() - 0.5) * 0.35 + (isZ ? 0.18 : 0),
                vy: -(0.45 + Math.random() * 0.35),
                age: -i * 0.14,
                life: 1.3 + Math.random() * 0.5,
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
            { target: 0.78, duration: 70, ease: "out" },
            { target: 1.12, duration: 130, ease: "out" },
            { target: 1.0,  duration: 170, ease: "inOut" }
        ]);
        buddy._startAnim("sx", [
            { target: 1.18, duration: 70, ease: "out" },
            { target: 0.94, duration: 130, ease: "out" },
            { target: 1.0,  duration: 170, ease: "inOut" }
        ]);
    }

    function doRoll(durationMs, turns) {
        if (buddy.reducedMotion) return;
        const t = turns || 1;
        buddy._roll = 0;
        buddy._startAnim("roll", [
            { target: Math.PI * 2 * t, duration: durationMs || 950, ease: "inOut" }
        ], function() {
            buddy._roll = 0;
        });
    }

    function triggerPoke() {
        if (buddy.reducedMotion) return;
        const now = buddy._nowSec();
        if (now < buddy._waveUntil) {
            buddy._waveUntil = 0;
            buddy._startAnim("hands", [{ target: 0, duration: 150, ease: "inOut" }]);
        }
        if (buddy.effectiveState === "dizzy") return;
        const recent = buddy._slapTimes.filter(ts => (now - ts) < 1.7);
        recent.push(now);
        buddy._slapTimes = recent;
        buddy.squash();
        if (recent.length >= 3) {
            buddy._slapTimes = [];
            buddy._dizzyActive = true;
            buddy.doRoll(1300, 2);
            dizzyResetTimer.restart();
        } else {
            buddy._eyeOverride = "line";
            buddy._eyeOverrideUntil = now + 0.8;
            buddy._wakeEngine();
        }
    }

    function triggerGreet() {
        if (buddy.reducedMotion) return;
        const now = buddy._nowSec();
        buddy._waveStart = now;
        buddy._waveUntil = now + 1.55;
        buddy._startAnim("hands", [{ target: 1.0, duration: 120, ease: "out" }]);
        buddy._startAnim("oy", [
            { target: -0.28, duration: 130, ease: "out" },
            { target:  0.03, duration: 160, ease: "inOut" },
            { target: -0.22, duration: 120, ease: "out" },
            { target:  0.02, duration: 150, ease: "inOut" },
            { target: -0.14, duration: 110, ease: "out" },
            { target:  0.0,  duration: 180, ease: "back" }
        ]);
        buddy._startAnim("sy", [
            { target: 0.78, duration: 75,  ease: "out" },
            { target: 1.18, duration: 130, ease: "out" },
            { target: 0.84, duration: 160, ease: "inOut" },
            { target: 1.14, duration: 120, ease: "out" },
            { target: 0.88, duration: 150, ease: "inOut" },
            { target: 1.0,  duration: 200, ease: "back" }
        ]);
        buddy._startAnim("sx", [
            { target: 1.18, duration: 75,  ease: "out" },
            { target: 0.88, duration: 130, ease: "out" },
            { target: 1.10, duration: 160, ease: "inOut" },
            { target: 0.91, duration: 120, ease: "out" },
            { target: 1.07, duration: 150, ease: "inOut" },
            { target: 1.0,  duration: 200, ease: "back" }
        ]);
        buddy._startAnim("blush", [
            { target: 0.7, duration: 250, ease: "out" },
            { target: 0.7, duration: 1200, ease: "lin" },
            { target: 0.0, duration: 400, ease: "inOut" }
        ]);
        greetRetractTimer.restart();
    }

    function triggerPet() {
        if (buddy.reducedMotion) return;
        const now = buddy._nowSec();
        if (now < buddy._petCooldownUntil || buddy.effectiveState === "sleeping" || buddy.effectiveState === "dizzy") {
            return;
        }
        buddy._petCooldownUntil = now + 1.65;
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
            { target: -0.14, duration: 120, ease: "out" },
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
        if (st === "tool" || st === "working") {
            return { col: [0.231, 0.620, 1.0], tint: 0.72, eye: "pill", badge: "dots", bounces: false, scans: false, breathes: false, zz: false, sweat: false, look: null, tilt: 0 };
        }
        if (st === "thinking") {
            return { col: [0.545, 0.361, 0.965], tint: 0.72, eye: "pill", badge: "dots", bounces: false, scans: false, breathes: false, zz: false, sweat: false, look: { x: 0.55, y: 0.55 }, tilt: 0 };
        }
        if (st === "searching") {
            return { col: [0.388, 0.396, 0.949], tint: 0.72, eye: "pill", badge: "dots", bounces: false, scans: true, breathes: false, zz: false, sweat: false, look: null, tilt: 0 };
        }
        if (st === "approval") {
            return { col: [0.961, 0.647, 0.141], tint: 0.78, eye: "wide", badge: "bang", bounces: true, scans: false, breathes: false, zz: false, sweat: false, look: null, tilt: 0 };
        }
        if (st === "question") {
            return { col: [0.133, 0.827, 0.933], tint: 0.75, eye: "pill", badge: "question", bounces: false, scans: false, breathes: false, zz: false, sweat: false, look: null, tilt: 0.17 };
        }
        if (st === "error") {
            return { col: [0.957, 0.314, 0.369], tint: 0.78, eye: "flat", badge: "dot", bounces: false, scans: false, breathes: false, zz: false, sweat: false, look: null, tilt: 0 };
        }
        if (st === "done") {
            return { col: [0.204, 0.831, 0.600], tint: 0.35, eye: "happy", badge: "dot", bounces: false, scans: false, breathes: false, zz: false, sweat: false, look: null, tilt: 0 };
        }
        if (st === "sleeping") {
            return { col: [0.580, 0.635, 0.722], tint: 0.32, eye: "closed", badge: "", bounces: false, scans: false, breathes: false, zz: false, sweat: false, look: null, tilt: 0 };
        }
        if (st === "dizzy") {
            return { col: [0.957, 0.447, 0.714], tint: 0.70, eye: "spiral", badge: "", bounces: false, scans: false, breathes: false, zz: false, sweat: false, look: null, tilt: 0 };
        }
        return { col: [0.902, 0.914, 0.933], tint: 0.0, eye: "pill", badge: "", bounces: false, scans: false, breathes: buddy.pointerActive, zz: false, sweat: false, look: null, tilt: 0 };
    }

    function _applyStaticState() {
        const cfg = buddy._stateConfig(buddy.effectiveState);
        buddy._col = cfg.col.slice();
        buddy._colT = cfg.col.slice();
        buddy._tint = cfg.tint;
        buddy._tintT = cfg.tint;
        buddy._tilt = cfg.tilt;
        buddy._tgTilt = cfg.tilt;
        buddy._yaw = cfg.look ? cfg.look.x * 0.55 : 0;
        buddy._pitch = cfg.look ? cfg.look.y * 0.5 : 0;
        buddy._roll = 0;
        buddy._ox = 0;
        buddy._oy = 0;
        buddy._sx = 1.0;
        buddy._sy = 1.0;
        buddy._open = 1.0;
        buddy._es = 1.0;
        buddy._badgeKind = cfg.badge;
        buddy._badgeColor = cfg.col.slice();
        buddy._badgeS = cfg.badge !== "" ? 1.0 : 0.0;
        buddy._hands = buddy.effectiveState === "approval" ? 1.0 : 0.0;
    }

    onEffectiveStateChanged: {
        const st = buddy.effectiveState;
        const cfg = buddy._stateConfig(st);
        if (buddy.reducedMotion) {
            buddy._applyStaticState();
            buddyCanvas.requestPaint();
            return;
        }
        buddy._colT = cfg.col.slice();
        buddy._tintT = cfg.tint;
        buddy._tgTilt = cfg.tilt;
        buddy._badgeKind = cfg.badge;
        buddy._badgeColor = cfg.col.slice();
        if (cfg.badge !== "") {
            buddy._startAnim("badgeS", [{ target: 1.0, duration: 260, ease: "back" }]);
        } else {
            buddy._startAnim("badgeS", [{ target: 0.0, duration: 120, ease: "inOut" }]);
        }

        if (st === "approval") {
            buddy._startAnim("oy", [
                { target: -0.20, duration: 150, ease: "out" },
                { target:  0.0,  duration: 300, ease: "back" }
            ]);
            buddy._startAnim("hands", [{ target: 1.0, duration: 150, ease: "out" }]);
        } else {
            if (buddy._nowSec() >= buddy._waveUntil && buddy._hands > 0.01) {
                buddy._startAnim("hands", [{ target: 0.0, duration: 180, ease: "inOut" }]);
            }
        }

        if (st === "done") {
            buddy.doRoll(950, 1);
            doneSparkTimer.restart();
        } else if (st === "dizzy") {
            buddy.doRoll(1300, 2);
        } else if (st === "error") {
            buddy._startAnim("ox", [
                { target:  0.08, duration: 50, ease: "out" },
                { target: -0.08, duration: 70, ease: "inOut" },
                { target:  0.05, duration: 70, ease: "inOut" },
                { target:  0.0,  duration: 90, ease: "out" }
            ]);
        } else if (st !== "idle") {
            if (st !== "sleeping") buddy.blink();
        }
        if (st !== "sleeping" && !blinkWakeTimer.running) {
            buddy._scheduleNextBlink();
        }
        buddy._wakeEngine();
    }

    onLookXChanged: buddy._wakeEngine()
    onLookYChanged: buddy._wakeEngine()
    onPointerActiveChanged: buddy._wakeEngine()
    onBusyLevelChanged: buddy._wakeEngine()
    onVisibleChanged: {
        if (visible && !reducedMotion) {
            buddy._wakeEngine();
            if (buddy.effectiveState !== "sleeping") buddy._scheduleNextBlink();
        } else {
            buddy._engineActive = false;
            blinkWakeTimer.stop();
        }
    }
    onReducedMotionChanged: {
        if (reducedMotion) {
            buddy._engineActive = false;
            buddy._applyStaticState();
        } else {
            buddy._wakeEngine();
        }
        buddyCanvas.requestPaint();
    }

    Component.onCompleted: {
        if (buddy.reducedMotion) {
            buddy._applyStaticState();
        } else {
            buddy._applyStaticState();
            buddy._scheduleNextBlink();
        }
        buddyCanvas.requestPaint();
    }

    Timer {
        id: blinkWakeTimer
        running: false
        onTriggered: {
            if (buddy.visible && !buddy.reducedMotion && buddy.effectiveState !== "sleeping" && buddy.effectiveState !== "dizzy") {
                buddy.blink();
                if (Math.random() < 0.22) {
                    doubleBlinkTimer.restart();
                }
                if (buddy.effectiveState === "idle" && !buddy.pointerActive && Math.random() < 0.35) {
                    buddy._idleGlanceX = (Math.random() - 0.5) * 0.95;
                    buddy._idleGlanceY = (Math.random() - 0.3) * 0.38;
                    buddy._idleGlanceUntil = buddy._nowSec() + 0.95;
                    buddy._wakeEngine();
                }
            }
            if (buddy.visible && !buddy.reducedMotion && buddy.effectiveState !== "sleeping") {
                buddy._scheduleNextBlink();
            }
        }
    }

    Timer {
        id: doubleBlinkTimer
        interval: 230
        onTriggered: buddy.blink()
    }

    Timer {
        id: doneSparkTimer
        interval: 500
        onTriggered: {
            if (buddy.effectiveState === "done") buddy._emit("spark", 5);
        }
    }

    Timer {
        id: greetRetractTimer
        interval: 1550
        onTriggered: {
            buddy._waveUntil = 0;
            buddy._startAnim("hands", [{ target: 0.0, duration: 200, ease: "inOut" }]);
            buddy._eyeOverride = "happy";
            buddy._eyeOverrideUntil = buddy._nowSec() + 0.32;
            buddy._wakeEngine();
        }
    }

    Timer {
        id: dizzyResetTimer
        interval: 2100
        onTriggered: {
            buddy._dizzyActive = false;
            buddy.squash();
            buddy._wakeEngine();
        }
    }

    // 60fps simulation timer active strictly while tweens, particles, pointer tracking,
    // or non-idle animations are in flight; pauses automatically at idle rest.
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

            // Advance active keyframe tweens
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

            // Expire temporary eye override
            if (buddy._eyeOverride !== "" && now > buddy._eyeOverrideUntil) {
                buddy._eyeOverride = "";
            }

            // Compute spherical look targets
            let ty = buddy.lookX * 0.62;
            let tp = buddy.lookY * 0.50;
            if (!buddy.pointerActive && st === "idle" && now < buddy._idleGlanceUntil) {
                ty = buddy._idleGlanceX * 0.55;
                tp = buddy._idleGlanceY * 0.40;
            }
            if (cfg.look) {
                ty = ty * 0.35 + cfg.look.x * 0.55;
                tp = tp * 0.30 + cfg.look.y * 0.50;
            }
            if (cfg.scans) {
                ty = Math.sin(t * 2.6) * 0.60;
                tp = -0.06;
            }
            if (st === "sleeping") { ty = 0; tp = -0.14; }
            if (st === "dizzy") { ty = Math.sin(t * 9.0) * 0.25; }

            let tgTilt = cfg.tilt;
            if (now >= buddy._waveStart && now < buddy._waveUntil) {
                const wt = now - buddy._waveStart;
                tgTilt = -0.06 + Math.sin(2 * Math.PI * 1.2 * wt) * 0.07;
            }

            const bounce = cfg.bounces ? -Math.abs(Math.sin(t * 5.2)) * 0.07 : 0.0;
            if (!lkMap["oy"]) {
                buddy._oy += (bounce - buddy._oy) * (1 - Math.pow(0.0008, dt));
            }

            let tgSy = 1.0;
            let tgSx = 1.0;
            if (cfg.breathes) {
                tgSy = 1.0 + Math.sin(t * 1.8) * 0.035;
                tgSx = 1.0 - Math.sin(t * 1.8) * 0.020;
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

            // Ambient particles (Zzz / busy sweat)
            if (now - buddy._lastAmbient > 1.35) {
                buddy._lastAmbient = now;
                if (cfg.zz) buddy._emit("z", 1);
                if (buddy.busyLevel > 0.65 && st !== "sleeping" && Math.random() < 0.55) {
                    buddy._emit("sweat", 1);
                }
            }

            // Advance particles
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

            // Settle engine back to 0% CPU when strictly at rest (idle or sleeping)
            const hasTw = Object.keys(buddy._tweens).length > 0;
            const restingState = (st === "idle" || st === "sleeping");
            const settled = !hasTw
                && buddy._particles.length === 0
                && buddy._eyeOverride === ""
                && now >= buddy._idleGlanceUntil
                && !buddy.pointerActive
                && !cfg.scans
                && !cfg.bounces
                && !cfg.breathes
                && !cfg.zz
                && restingState
                && Math.abs(buddy._yaw - ty) < 0.004
                && Math.abs(buddy._pitch - tp) < 0.004
                && Math.abs(buddy._tilt - tgTilt) < 0.004
                && Math.abs(buddy._sx - 1.0) < 0.004
                && Math.abs(buddy._sy - 1.0) < 0.004
                && Math.abs(buddy._oy) < 0.004
                && Math.abs(buddy._tint - buddy._tintT) < 0.01
                && (Math.abs(buddy._col[0] - buddy._colT[0]) + Math.abs(buddy._col[1] - buddy._colT[1]) + Math.abs(buddy._col[2] - buddy._colT[2])) < 0.02;
            if (settled) {
                buddy._engineActive = false;
            }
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

        function drawEyeShape(ctx, shape, w, h, open, sd, R, now) {
            const ink = "#1A1412";
            ctx.fillStyle = ink;
            ctx.strokeStyle = ink;

            if (shape === "wide") {
                drawEyeShape(ctx, "pill", w * 1.16, h * 1.12, open, sd, R, now);
                return;
            }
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
                ctx.lineWidth = Math.max(1.4, w * 0.5);
                ctx.lineCap = "round";
                ctx.stroke();
                return;
            }
            if (shape === "closed") {
                ctx.beginPath();
                ctx.arc(0, h * 0.05, w * 0.5, 0.35, Math.PI - 0.35, false);
                ctx.lineWidth = Math.max(1.2, w * 0.32);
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
                ctx.lineWidth = Math.max(1.1, w * 0.24);
                ctx.lineCap = "round";
                ctx.stroke();
                return;
            }
            if (shape === "tired") {
                fillRoundedPill(ctx, -w / 2, -h * 0.02, w, h * 0.38, w / 2);
                fillRoundedPill(ctx, -w * 0.62, -h * 0.10, w * 1.24, w * 0.22, w * 0.11);
                return;
            }
            if (shape === "heart") {
                drawHeart(ctx, w * 1.2);
                ctx.fillStyle = "#FF4D6D";
                ctx.fill();
                return;
            }
            if (shape === "star") {
                drawStar(ctx, w * 1.05, w * 0.46);
                ctx.fillStyle = "#F7B32B";
                ctx.fill();
                return;
            }
            // Fallback pill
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
            const cy = H / 2 + buddy._oy * R + R * 0.06;
            const now = buddy._nowSec();

            // 1. Peeking oval hands behind body (when raised/waving)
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
                        const wY = -hhB * 0.16 - Math.sin(13 * wt) * 0.14 * bodyH;
                        lx = lx + (wX - lx) * easeR;
                        ly = ly + (wY - ly) * easeR;
                        hRot = (-0.5 + Math.sin(13 * wt) * 0.35) * easeR;
                    } else if (hi > 0 && buddy.effectiveState === "approval") {
                        const apT = (now - buddy._t0);
                        lx = hwB * 1.05 + Math.cos(apT * 8) * 0.04 * bodyH;
                        ly = -hhB * 0.22 - Math.sin(apT * 8) * 0.12 * bodyH;
                        hRot = -0.45 + Math.sin(apT * 8) * 0.3;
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
                    ctx.strokeStyle = "rgba(0,0,0,0.12)";
                    ctx.lineWidth = 1;
                    ctx.stroke();
                    ctx.restore();
                }
            }

            // 2. Main 3D squircle body transform
            ctx.save();
            ctx.translate(cx, cy);
            if (buddy._tilt !== 0) ctx.rotate(buddy._tilt);
            ctx.scale(buddy._sx, buddy._sy);

            buildMochiPath(ctx, rx, ry);

            // Base pearl diagonal sphere gradient (#EDEDEF -> #C4C5CA)
            const bgGrad = ctx.createLinearGradient(rx * 0.7, -ry * 0.85, -rx * 0.8, ry * 0.9);
            bgGrad.addColorStop(0, "rgb(237, 237, 239)");
            bgGrad.addColorStop(1, "rgb(196, 197, 202)");
            ctx.fillStyle = bgGrad;
            ctx.fill();

            // Smooth bottom-up state color tint glow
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

            // 3D sphere dark edge depth vignette
            const rimGrad = ctx.createRadialGradient(0, 0, R * 0.15, 0, 0, R * 1.25);
            rimGrad.addColorStop(0, "rgba(0,0,0,0)");
            rimGrad.addColorStop(0.6, "rgba(0,0,0,0)");
            rimGrad.addColorStop(1, "rgba(0,0,0,0.22)");
            ctx.fillStyle = rimGrad;
            ctx.fill();

            // Glossy top-right highlight
            const hlGrad = ctx.createRadialGradient(rx * 0.34, -ry * 0.46, 0, rx * 0.34, -ry * 0.46, R * 0.42);
            hlGrad.addColorStop(0, "rgba(255,255,255,0.58)");
            hlGrad.addColorStop(1, "rgba(255,255,255,0)");
            ctx.fillStyle = hlGrad;
            ctx.fill();

            // Clip inner features (blush & projected 3D eyes) inside squircle contour
            ctx.save();
            ctx.clip();

            // Cheek blush with 3D yaw shift
            const blushVal = Math.max(buddy._blush, buddy._tint * 0.5);
            if (blushVal > 0.01) {
                const yawShift = Math.sin(buddy._yaw) * rx * 0.8;
                ctx.fillStyle = "rgba(255, 120, 150, " + (0.5 * blushVal).toFixed(3) + ")";
                for (let bsd = -1; bsd <= 1; bsd += 2) {
                    const bx = bsd * rx * 0.55 + yawShift;
                    const by = ry * 0.20;
                    ctx.beginPath();
                    ctx.ellipse(bx - R * 0.17, by - R * 0.10, R * 0.34, R * 0.20);
                    ctx.fill();
                }
            }

            // 3D Spherical Eye Projection (`mEyeFrames` + `roll` pitch tumble!)
            const cfg = buddy._stateConfig(buddy.effectiveState);
            const eyeShape = buddy._eyeOverride !== "" ? buddy._eyeOverride : cfg.eye;
            let rawPitch = -0.12 + buddy._pitch + buddy._roll;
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
                drawEyeShape(ctx, eyeShape, ew, eh, buddy._open, sd, R, now);
                ctx.restore();
            }

            ctx.restore(); // end clip
            ctx.restore(); // end main body transform

            // 3. Corner status badge (top-left of squircle)
            if (buddy._badgeKind !== "" && buddy._badgeS > 0.02) {
                const bs = buddy._badgeS;
                const bx = cx - R * 0.76 * buddy._sx;
                const by = cy - R * 0.72 * buddy._sy;
                const bcr = Math.round(buddy._badgeColor[0] * 255);
                const bcg = Math.round(buddy._badgeColor[1] * 255);
                const bcb = Math.round(buddy._badgeColor[2] * 255);
                const bColCss = "rgb(" + bcr + "," + bcg + "," + bcb + ")";

                ctx.save();
                ctx.translate(bx, by);
                ctx.scale(bs, bs);

                if (buddy._badgeKind === "dots") {
                    const pw = R * 0.74;
                    const ph = R * 0.36;
                    ctx.fillStyle = bColCss;
                    fillRoundedPill(ctx, -pw / 2, -ph / 2, pw, ph, ph / 2);
                    for (let d = 0; d < 3; d++) {
                        const phase = ((now * 2.4 - d * 0.22) % 1 + 1) % 1;
                        const dotR = Math.max(1.0, R * 0.06 * (1 + 0.4 * Math.max(0, Math.sin(phase * Math.PI * 2))));
                        ctx.beginPath();
                        ctx.arc((d - 1) * R * 0.18, 0, dotR, 0, Math.PI * 2);
                        ctx.fillStyle = "#FFFFFF";
                        ctx.fill();
                    }
                } else if (buddy._badgeKind === "bang" || buddy._badgeKind === "question") {
                    ctx.beginPath();
                    ctx.arc(0, 0, R * 0.33, 0, Math.PI * 2);
                    ctx.fillStyle = "#11111B";
                    ctx.fill();
                    ctx.beginPath();
                    ctx.arc(0, 0, R * 0.26, 0, Math.PI * 2);
                    ctx.fillStyle = bColCss;
                    ctx.fill();
                    ctx.fillStyle = "#FFFFFF";
                    ctx.font = "900 " + Math.max(8, Math.round(R * 0.40)) + "px sans-serif";
                    ctx.textAlign = "center";
                    ctx.textBaseline = "middle";
                    ctx.fillText(buddy._badgeKind === "bang" ? "!" : "?", 0, R * 0.03);
                } else if (buddy._badgeKind === "dot") {
                    ctx.beginPath();
                    ctx.arc(0, 0, R * 0.20, 0, Math.PI * 2);
                    ctx.fillStyle = "#11111B";
                    ctx.fill();
                    ctx.beginPath();
                    ctx.arc(0, 0, R * 0.135, 0, Math.PI * 2);
                    ctx.fillStyle = bColCss;
                    ctx.fill();
                }

                ctx.restore();
            }

            // 4. Particles (sparks, hearts, stars, sweat drops, floating Zzz)
            for (let pi = 0; pi < buddy._particles.length; pi++) {
                const pt = buddy._particles[pi];
                if (pt.age <= 0) continue;
                const k = pt.age / pt.life;
                const alpha = k < 0.2 ? k / 0.2 : Math.max(0, 1 - (k - 0.2) / 0.8);
                const px = cx + (pt.x + pt.vx * pt.age) * R * 1.25;
                const py = cy + (pt.y + pt.vy * pt.age) * R * 1.25;
                const sz = Math.max(2.0, R * pt.size * (1 + k * 0.4));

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
                } else if (pt.kind === "sweat") {
                    ctx.beginPath();
                    ctx.moveTo(0, -sz);
                    ctx.quadraticCurveTo(sz * 0.8, sz * 0.2, 0, sz * 0.6);
                    ctx.quadraticCurveTo(-sz * 0.8, sz * 0.2, 0, -sz);
                    ctx.fillStyle = "#7CC7FF";
                    ctx.fill();
                } else if (pt.kind === "z") {
                    ctx.fillStyle = "rgb(209, 219, 235)";
                    ctx.font = "bold " + Math.max(7, Math.round(sz * 1.8)) + "px sans-serif";
                    ctx.textAlign = "center";
                    ctx.textBaseline = "middle";
                    ctx.fillText("z", 0, 0);
                }

                ctx.restore();
            }
        }
    }
}
