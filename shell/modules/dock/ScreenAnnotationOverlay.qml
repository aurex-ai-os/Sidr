pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import "../../themes"

PanelWindow {
    id: overlayWin

    property var configStore: null
    readonly property bool reducedMotion: Tokens.reducedMotion || (configStore ? (configStore.reducedMotion || configStore.potatoMode) : false)
    property var annotations: []
    property var timelineBeats: []
    property int currentBeatIndex: 0
    property string walkthroughTitle: ""
    property string narrationText: ""
    property bool waitForUser: false
    property bool penMode: false
    property real penX0: 0
    property real penY0: 0
    property real penX1: 0
    property real penY1: 0
    property bool penDragging: false

    signal penRegionCaptured(string geometryStr)

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }
    exclusionMode: ExclusionMode.Ignore
    color: "transparent"
    visible: overlayWin.annotations.length > 0 || overlayWin.waitForUser || overlayWin.penMode

    // Pass-through mask except when interactive walkthrough bar or pen-lasso capture is active
    mask: Region {
        item: overlayWin.penMode
              ? penSurface
              : (overlayWin.waitForUser ? walkthroughBar : passThroughAnchor)
    }

    Item { id: passThroughAnchor; width: 0; height: 0 }

    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "ai-native-shell-screen-annotation"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    function resolveColor(tokenStr) {
        const s = String(tokenStr || "accent").toLowerCase();
        if (s === "accent" || s === "mauve") return Tokens.accentMauve;
        if (s === "info" || s === "blue") return Tokens.blue;
        if (s === "warn" || s === "warning" || s === "yellow") return Tokens.yellow;
        if (s === "critical" || s === "error" || s === "red") return Tokens.red;
        if (s === "good" || s === "ok" || s === "green") return Tokens.green;
        if (/^#[0-9a-f]{6}([0-9a-f]{2})?$/.test(s)) return s;
        return Tokens.accentMauve;
    }

    function clear(targetId) {
        const tid = String(targetId || "");
        if (tid === "") {
            overlayWin.annotations = [];
            overlayWin.timelineBeats = [];
            overlayWin.waitForUser = false;
            overlayWin.narrationText = "";
        } else {
            const next = [];
            for (let i = 0; i < overlayWin.annotations.length; i++) {
                const it = overlayWin.annotations[i];
                if (it && String(it.id || "") !== tid) next.push(it);
            }
            overlayWin.annotations = next;
        }
    }

    function _normRegionsToMarks(regions, keepMarks, ttlMs) {
        const out = [];
        const sw = Math.max(800, overlayWin.width || 1920);
        const sh = Math.max(600, overlayWin.height || 1080);
        const expAt = keepMarks ? (Date.now() + 86400000) : (Date.now() + ttlMs);
        for (let i = 0; i < (regions || []).length; i++) {
            const r = regions[i];
            if (!r) continue;
            const nx = Number(r.x !== undefined ? r.x : 0.5);
            const ny = Number(r.y !== undefined ? r.y : 0.5);
            const nw = Number(r.width !== undefined ? r.width : (r.w !== undefined ? r.w : 0.12));
            const nh = Number(r.height !== undefined ? r.height : (r.h !== undefined ? r.h : 0.08));
            const entry = {
                id: String(r.id || ("p" + (i + 1))),
                kind: String(r.kind || "box").toLowerCase(),
                x: nx * sw,
                y: ny * sh,
                width: nw * sw,
                height: nh * sh,
                to_x: (r.x2 !== undefined && r.x2 !== null) ? (Number(r.x2) * sw) : (nx * sw + nw * sw),
                to_y: (r.y2 !== undefined && r.y2 !== null) ? (Number(r.y2) * sh) : (ny * sh + nh * sh),
                points: Array.isArray(r.points) ? r.points.map(function(pt) { return [Number(pt[0]) * sw, Number(pt[1]) * sh]; }) : [],
                step_num: r.step_num || null,
                label: String(r.label || ""),
                note: String(r.note || ""),
                color: String(r.color_role || r.severity || "accent"),
                expiresAt: expAt
            };
            out.push(entry);
        }
        return out;
    }

    function applyBeatAt(idx) {
        if (!Array.isArray(overlayWin.timelineBeats) || idx < 0 || idx >= overlayWin.timelineBeats.length) return;
        const beat = overlayWin.timelineBeats[idx];
        overlayWin.currentBeatIndex = idx;
        overlayWin.narrationText = String(beat.narration || "");
        overlayWin.waitForUser = !!beat.wait_for_user;
        overlayWin.annotations = overlayWin._normRegionsToMarks(beat.marks || [], overlayWin.waitForUser, 12000);
        if (!beat.wait_for_user && idx + 1 < overlayWin.timelineBeats.length) {
            beatTimer.interval = Math.max(150, Number(beat.pause_ms || 750));
            beatTimer.restart();
        }
    }

    Timer {
        id: beatTimer
        repeat: false
        onTriggered: overlayWin.applyBeatAt(overlayWin.currentBeatIndex + 1)
    }

    function handleEvent(evObj) {
        if (!evObj || typeof evObj !== "object") return false;
        const evType = String(evObj.type || evObj.event_type || "");
        if (evObj.stopped === true || evType === "screen.clear" || evType === "stop") {
            overlayWin.clear(evType === "screen.clear" ? String(evObj.id || "") : "");
            return evType === "screen.clear";
        }
        if (evType === "screen.pen") {
            overlayWin.penMode = evObj.active !== false;
            return true;
        }
        if (evType === "screen.annotation") {
            if (evObj.active === false) {
                overlayWin.clear("");
                return true;
            }
            overlayWin.walkthroughTitle = String(evObj.title || "Screen Walkthrough");
            if (Array.isArray(evObj.timeline) && evObj.timeline.length > 0) {
                overlayWin.timelineBeats = evObj.timeline;
                overlayWin.applyBeatAt(0);
            } else {
                overlayWin.timelineBeats = [];
                overlayWin.waitForUser = !!evObj.wait_for_user;
                overlayWin.annotations = overlayWin._normRegionsToMarks(evObj.regions || [], !!evObj.keep_marks, 9000);
            }
            return true;
        }
        if (evType !== "screen.annotate") return false;

        const ttlMs = Math.max(500, Math.min(30000, Number(evObj.ttl_ms || 4500)));
        const annId = String(evObj.id || "default").slice(0, 64);
        const wVal = Math.max(0, Number(evObj.width || 0));
        const hVal = Math.max(0, Number(evObj.height || 0));
        let kindVal = String(evObj.kind || "pointer").toLowerCase();
        if (kindVal === "pointer" && wVal > 0 && hVal > 0) {
            kindVal = "box";
        }

        const xVal = Number(evObj.x || 0);
        const yVal = Number(evObj.y || 0);
        const toXVal = (evObj.to_x !== undefined && evObj.to_x !== null)
                       ? Number(evObj.to_x)
                       : (xVal + (wVal > 0 ? wVal : 72));
        const toYVal = (evObj.to_y !== undefined && evObj.to_y !== null)
                       ? Number(evObj.to_y)
                       : (yVal + (hVal > 0 ? hVal : 36));

        const entry = {
            id: annId,
            kind: kindVal,
            x: xVal,
            y: yVal,
            width: wVal,
            height: hVal,
            to_x: toXVal,
            to_y: toYVal,
            label: String(evObj.label || "").slice(0, 140),
            color: String(evObj.color || "accent"),
            expiresAt: Date.now() + ttlMs
        };

        const filtered = [];
        for (let i = 0; i < overlayWin.annotations.length; i++) {
            const cur = overlayWin.annotations[i];
            if (cur && cur.id !== annId) filtered.push(cur);
        }
        filtered.push(entry);
        // Keep active callouts bounded on low-spec hardware.
        overlayWin.annotations = filtered.slice(-12);
        return true;
    }

    Timer {
        id: expiryTimer
        interval: 250
        repeat: true
        running: overlayWin.annotations.length > 0
        onTriggered: {
            const nowMs = Date.now();
            const kept = [];
            let changed = false;
            for (let i = 0; i < overlayWin.annotations.length; i++) {
                const it = overlayWin.annotations[i];
                if (it && Number(it.expiresAt || 0) > nowMs) {
                    kept.push(it);
                } else {
                    changed = true;
                }
            }
            if (changed) overlayWin.annotations = kept;
        }
    }

    Item {
        id: stage
        anchors.fill: parent

        Repeater {
            model: overlayWin.annotations

            delegate: Item {
                id: annItem
                required property var modelData

                readonly property string kind: String(annItem.modelData.kind || "pointer")
                readonly property bool isPointer: annItem.kind === "pointer" || annItem.kind === "dot"
                readonly property bool isBox: annItem.kind === "box" || annItem.kind === "highlight"
                readonly property bool isArrow: annItem.kind === "arrow"
                readonly property bool isCustomCanvas: !annItem.isPointer && !annItem.isBox && !annItem.isArrow && annItem.kind !== "label"
                readonly property color accentClr: overlayWin.resolveColor(annItem.modelData.color)
                readonly property string lblText: String(annItem.modelData.label || "")
                readonly property real baseX: Math.max(8, Math.min(Math.max(8, stage.width - 24), Number(annItem.modelData.x || 0)))
                readonly property real baseY: Math.max(8, Math.min(Math.max(8, stage.height - 24), Number(annItem.modelData.y || 0)))
                readonly property real boxW: Math.max(24, Math.min(stage.width - annItem.baseX - 8, Number(annItem.modelData.width || 120)))
                readonly property real boxH: Math.max(24, Math.min(stage.height - annItem.baseY - 8, Number(annItem.modelData.height || 64)))
                readonly property real targetX: Math.max(8, Math.min(Math.max(8, stage.width - 8), Number(annItem.modelData.to_x || (annItem.baseX + 72))))
                readonly property real targetY: Math.max(8, Math.min(Math.max(8, stage.height - 8), Number(annItem.modelData.to_y || (annItem.baseY + 36))))
                readonly property real arrowDx: annItem.targetX - annItem.baseX
                readonly property real arrowDy: annItem.targetY - annItem.baseY
                readonly property real arrowLen: Math.max(12, Math.sqrt(annItem.arrowDx * annItem.arrowDx + annItem.arrowDy * annItem.arrowDy))
                readonly property real arrowDeg: Math.atan2(annItem.arrowDy, annItem.arrowDx) * 180.0 / Math.PI

                anchors.fill: parent
                Accessible.role: Accessible.StaticText
                Accessible.name: annItem.lblText !== "" ? ("Screen annotation: " + annItem.lblText) : ("Screen " + annItem.kind)

                // Extended 22-mark Canvas renderer (ring, crosshair, underline, step, line, dim, callout, sketch, freehand, spot, pulse, badge, bracket, wipe, tag, path, wave, beam)
                Canvas {
                    visible: annItem.isCustomCanvas
                    anchors.fill: parent
                    onPaint: {
                        const ctx = getContext("2d");
                        ctx.clearRect(0, 0, width, height);
                        const k = annItem.kind;
                        const col = annItem.accentClr;
                        const bx = annItem.baseX, by = annItem.baseY;
                        const bw = annItem.boxW, bh = annItem.boxH;
                        const tx = annItem.targetX, ty = annItem.targetY;
                        const cx = bx + bw * 0.5, cy = by + bh * 0.5;
                        ctx.strokeStyle = col;
                        ctx.fillStyle = Qt.rgba(col.r, col.g, col.b, 0.16);
                        ctx.lineWidth = 2.4;

                        if (k === "ring" || k === "pulse" || k === "spot") {
                            const r = Math.max(18, Math.min(bw, bh) * 0.52);
                            if (k === "spot") {
                                ctx.fillStyle = Qt.rgba(Tokens.crust.r, Tokens.crust.g, Tokens.crust.b, 0.48);
                                ctx.fillRect(0, 0, width, height);
                                ctx.clearRect(Math.max(0, cx - r), Math.max(0, cy - r), r * 2, r * 2);
                            }
                            ctx.beginPath();
                            ctx.arc(cx, cy, r, 0, Math.PI * 2);
                            ctx.stroke();
                        } else if (k === "dim") {
                            ctx.fillStyle = Qt.rgba(Tokens.crust.r, Tokens.crust.g, Tokens.crust.b, 0.42);
                            ctx.fillRect(bx, by, bw, bh);
                        } else if (k === "crosshair") {
                            ctx.beginPath();
                            ctx.moveTo(cx - 18, cy); ctx.lineTo(cx + 18, cy);
                            ctx.moveTo(cx, cy - 18); ctx.lineTo(cx, cy + 18);
                            ctx.stroke();
                            ctx.beginPath(); ctx.arc(cx, cy, 12, 0, Math.PI * 2); ctx.stroke();
                        } else if (k === "underline" || k === "line" || k === "wave" || k === "beam") {
                            const yLine = (k === "underline") ? (by + bh) : by;
                            ctx.lineWidth = k === "beam" ? 6.0 : 2.6;
                            ctx.beginPath();
                            if (k === "wave") {
                                ctx.moveTo(bx, yLine);
                                for (let wx = 0; wx <= bw; wx += 8) {
                                    ctx.lineTo(bx + wx, yLine + Math.sin(wx * 0.3) * 4);
                                }
                            } else {
                                ctx.moveTo(bx, yLine);
                                ctx.lineTo(k === "line" ? tx : (bx + bw), k === "line" ? ty : yLine);
                            }
                            ctx.stroke();
                        } else if (k === "bracket") {
                            ctx.beginPath();
                            ctx.moveTo(bx + 12, by); ctx.lineTo(bx, by); ctx.lineTo(bx, by + bh); ctx.lineTo(bx + 12, by + bh);
                            ctx.moveTo(bx + bw - 12, by); ctx.lineTo(bx + bw, by); ctx.lineTo(bx + bw, by + bh); ctx.lineTo(bx + bw - 12, by + bh);
                            ctx.stroke();
                        } else if ((k === "freehand" || k === "path" || k === "sketch") && Array.isArray(annItem.modelData.points) && annItem.modelData.points.length >= 2) {
                            const pts = annItem.modelData.points;
                            ctx.beginPath();
                            ctx.moveTo(Number(pts[0][0]), Number(pts[0][1]));
                            for (let p = 1; p < pts.length; p++) {
                                ctx.lineTo(Number(pts[p][0]), Number(pts[p][1]));
                            }
                            ctx.stroke();
                        } else if (k === "step" || k === "badge") {
                            ctx.fillStyle = col;
                            ctx.beginPath();
                            ctx.arc(bx + 13, by + 13, 13, 0, Math.PI * 2);
                            ctx.fill();
                            ctx.fillStyle = Tokens.crust;
                            ctx.font = "bold 12px \"" + Tokens.fontMono + "\"";
                            ctx.textAlign = "center";
                            ctx.textBaseline = "middle";
                            ctx.fillText(String(annItem.modelData.step_num || "1"), bx + 13, by + 13);
                        } else {
                            // callout / tag / wipe fallback dashed frame
                            ctx.strokeRect(bx, by, bw, bh);
                        }
                    }
                }

                // 1. Region Box Highlight
                Rectangle {
                    visible: annItem.isBox
                    x: annItem.baseX
                    y: annItem.baseY
                    width: annItem.boxW
                    height: annItem.boxH
                    radius: 8
                    color: Qt.rgba(annItem.accentClr.r, annItem.accentClr.g, annItem.accentClr.b, 0.12)
                    border.width: 2
                    border.color: annItem.accentClr
                }

                // 2. Pointer Target & Subtle Ripple
                Item {
                    visible: annItem.isPointer
                    x: annItem.baseX - 18
                    y: annItem.baseY - 18
                    width: 36
                    height: 36

                    Rectangle {
                        id: rippleRing
                        anchors.centerIn: parent
                        width: 28
                        height: 28
                        radius: 14
                        color: "transparent"
                        border.width: 2
                        border.color: annItem.accentClr
                        opacity: overlayWin.reducedMotion ? 0.55 : 0.75

                        SequentialAnimation {
                            running: annItem.isPointer && overlayWin.visible && !overlayWin.reducedMotion
                            loops: Animation.Infinite
                            ParallelAnimation {
                                NumberAnimation { target: rippleRing; property: "scale"; from: 0.75; to: 1.55; duration: 950; easing.type: Easing.OutCubic }
                                NumberAnimation { target: rippleRing; property: "opacity"; from: 0.80; to: 0.05; duration: 950; easing.type: Easing.OutCubic }
                            }
                            PauseAnimation { duration: 150 }
                        }
                    }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 12
                        height: 12
                        radius: 6
                        color: annItem.accentClr
                        border.width: 2
                        border.color: Tokens.textPrimary
                    }
                }

                // 3. Directional Arrow Indicator
                Item {
                    visible: annItem.isArrow
                    x: annItem.baseX
                    y: annItem.baseY

                    Rectangle {
                        id: arrowShaft
                        x: 0
                        y: -1.5
                        width: annItem.arrowLen
                        height: 3
                        radius: 1.5
                        color: annItem.accentClr
                        transform: Rotation {
                            origin.x: 0
                            origin.y: 1.5
                            angle: annItem.arrowDeg
                        }
                    }

                    Rectangle {
                        x: annItem.arrowDx - 6
                        y: annItem.arrowDy - 6
                        width: 12
                        height: 12
                        radius: 6
                        color: annItem.accentClr
                        border.width: 2
                        border.color: Tokens.textPrimary
                    }
                }

                // 4. Callout Label Pill
                Rectangle {
                    visible: annItem.lblText !== ""
                    readonly property real prefX: annItem.isBox
                                                  ? annItem.baseX
                                                  : (annItem.isArrow ? annItem.baseX : (annItem.baseX + 16))
                    readonly property real prefY: annItem.isBox
                                                  ? (annItem.baseY >= 34 ? (annItem.baseY - 28) : (annItem.baseY + 6))
                                                  : (annItem.baseY - 12)
                    x: Math.max(8, Math.min(stage.width - width - 8, prefX))
                    y: Math.max(8, Math.min(stage.height - height - 8, prefY))
                    width: Math.min(280, lblRow.implicitWidth + 16)
                    height: 24
                    radius: 8
                    color: Qt.rgba(Tokens.mantle.r, Tokens.mantle.g, Tokens.mantle.b, 0.92)
                    border.width: 1
                    border.color: annItem.accentClr

                    Row {
                        id: lblRow
                        anchors.centerIn: parent
                        spacing: 6

                        Rectangle {
                            width: 6
                            height: 6
                            radius: 3
                            anchors.verticalCenter: parent.verticalCenter
                            color: annItem.accentClr
                        }

                        Text {
                            text: annItem.lblText
                            width: Math.min(248, implicitWidth)
                            font.family: Tokens.fontSans
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            color: Tokens.text
                            elide: Text.ElideRight
                        }
                    }
                }
            }
        }

        // Interactive Walkthrough Wait-For-User Floating Pill (Tokens.glassElevated)
        Rectangle {
            id: walkthroughBar
            visible: overlayWin.waitForUser
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 96
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(540, wtRow.implicitWidth + 28)
            height: 44
            radius: 22
            color: Tokens.glassElevated
            border.color: Tokens.accentMauve
            border.width: 1

            RowLayout {
                id: wtRow
                anchors.centerIn: parent
                spacing: 12

                Text {
                    text: overlayWin.narrationText !== "" ? overlayWin.narrationText : (overlayWin.walkthroughTitle + " — ready for next step")
                    font.family: Tokens.fontSans
                    font.pixelSize: 12
                    color: Tokens.text
                    elide: Text.ElideRight
                    Layout.maximumWidth: 320
                }

                Rectangle {
                    visible: overlayWin.currentBeatIndex + 1 < overlayWin.timelineBeats.length
                    implicitWidth: nextBtnTxt.implicitWidth + 16
                    implicitHeight: 28
                    radius: 14
                    color: Tokens.mauve
                    Text {
                        id: nextBtnTxt
                        anchors.centerIn: parent
                        text: "Next Step"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                        color: Tokens.crust
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: overlayWin.applyBeatAt(overlayWin.currentBeatIndex + 1)
                    }
                }

                Rectangle {
                    implicitWidth: doneBtnTxt.implicitWidth + 16
                    implicitHeight: 28
                    radius: 14
                    color: Tokens.surface1
                    border.color: Tokens.rimSubtle
                    border.width: 1
                    Text {
                        id: doneBtnTxt
                        anchors.centerIn: parent
                        text: "Done"
                        font.family: Tokens.fontSans
                        font.pixelSize: 11
                        color: Tokens.text
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: overlayWin.clear("")
                    }
                }
            }
        }

        // Pen / Circle-to-OCR Drag Capture Overlay (triggered when penMode == true)
        Item {
            id: penSurface
            visible: overlayWin.penMode
            anchors.fill: parent

            Rectangle {
                anchors.fill: parent
                color: Qt.rgba(Tokens.crust.r, Tokens.crust.g, Tokens.crust.b, 0.25)
            }

            Rectangle {
                visible: overlayWin.penDragging
                x: Math.min(overlayWin.penX0, overlayWin.penX1)
                y: Math.min(overlayWin.penY0, overlayWin.penY1)
                width: Math.max(8, Math.abs(overlayWin.penX1 - overlayWin.penX0))
                height: Math.max(8, Math.abs(overlayWin.penY1 - overlayWin.penY0))
                radius: 10
                color: Qt.rgba(Tokens.mauve.r, Tokens.mauve.g, Tokens.mauve.b, 0.16)
                border.color: Tokens.mauve
                border.width: 2
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.CrossCursor
                onPressed: function(mouse) {
                    overlayWin.penX0 = mouse.x;
                    overlayWin.penY0 = mouse.y;
                    overlayWin.penX1 = mouse.x;
                    overlayWin.penY1 = mouse.y;
                    overlayWin.penDragging = true;
                }
                onPositionChanged: function(mouse) {
                    if (!overlayWin.penDragging) return;
                    overlayWin.penX1 = mouse.x;
                    overlayWin.penY1 = mouse.y;
                }
                onReleased: {
                    overlayWin.penDragging = false;
                    const gx = Math.round(Math.min(overlayWin.penX0, overlayWin.penX1));
                    const gy = Math.round(Math.min(overlayWin.penY0, overlayWin.penY1));
                    const gw = Math.max(16, Math.round(Math.abs(overlayWin.penX1 - overlayWin.penX0)));
                    const gh = Math.max(16, Math.round(Math.abs(overlayWin.penY1 - overlayWin.penY0)));
                    overlayWin.penMode = false;
                    overlayWin.penRegionCaptured(gx + "," + gy + " " + gw + "x" + gh);
                }
            }
        }
    }
}
