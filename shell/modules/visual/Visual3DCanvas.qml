pragma ComponentBehavior: Bound
import QtQuick
import "../../themes"

// Pure QML 2D-projected 3D wireframe/solid scene viewer with pointer drag orbit
Item {
    id: view3d
    property var blockData: ({})
    property real yawDeg: (blockData && blockData.yaw_deg !== undefined) ? Number(blockData.yaw_deg) : 32.0
    property real pitchDeg: (blockData && blockData.pitch_deg !== undefined) ? Number(blockData.pitch_deg) : 22.0
    property real _dragStartX: 0
    property real _dragStartY: 0

    implicitHeight: 190
    onBlockDataChanged: {
        yawDeg = (blockData && blockData.yaw_deg !== undefined) ? Number(blockData.yaw_deg) : 32.0;
        pitchDeg = (blockData && blockData.pitch_deg !== undefined) ? Number(blockData.pitch_deg) : 22.0;
        canvas3d.requestPaint();
    }
    onYawDegChanged: canvas3d.requestPaint()
    onPitchDegChanged: canvas3d.requestPaint()

    Rectangle {
        anchors.fill: parent
        radius: 8
        color: Tokens.glassRecessed
        border.color: Tokens.rimSubtle
        border.width: 1

        Canvas {
            id: canvas3d
            anchors.fill: parent
            anchors.margins: 6

            function projectPt(px, py, pz, cx, cy, scalePx, cyaw, syaw, cpitch, spitch) {
                const rx = px * cyaw - pz * syaw;
                const rz = px * syaw + pz * cyaw;
                const ry = py * cpitch - rz * spitch;
                const rz2 = py * spitch + rz * cpitch;
                const persp = 4.2 / Math.max(1.4, 4.2 + rz2);
                return { x: cx + rx * scalePx * persp, y: cy - ry * scalePx * persp, z: rz2 };
            }

            onPaint: {
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                const cx = width * 0.5;
                const cy = height * 0.54;
                const scalePx = Math.min(width, height) * 0.24;
                const yr = view3d.yawDeg * Math.PI / 180.0;
                const pr = view3d.pitchDeg * Math.PI / 180.0;
                const cyaw = Math.cos(yr), syaw = Math.sin(yr);
                const cpitch = Math.cos(pr), spitch = Math.sin(pr);

                // Ground grid
                ctx.strokeStyle = Qt.rgba(Tokens.overlay0.r, Tokens.overlay0.g, Tokens.overlay0.b, 0.22);
                ctx.lineWidth = 1;
                for (let g = -2; g <= 2; g++) {
                    const pA = projectPt(g * 0.6, -0.8, -1.2, cx, cy, scalePx, cyaw, syaw, cpitch, spitch);
                    const pB = projectPt(g * 0.6, -0.8, 1.2, cx, cy, scalePx, cyaw, syaw, cpitch, spitch);
                    ctx.beginPath(); ctx.moveTo(pA.x, pA.y); ctx.lineTo(pB.x, pB.y); ctx.stroke();
                    const pC = projectPt(-1.2, -0.8, g * 0.6, cx, cy, scalePx, cyaw, syaw, cpitch, spitch);
                    const pD = projectPt(1.2, -0.8, g * 0.6, cx, cy, scalePx, cyaw, syaw, cpitch, spitch);
                    ctx.beginPath(); ctx.moveTo(pC.x, pC.y); ctx.lineTo(pD.x, pD.y); ctx.stroke();
                }

                const parts = (view3d.blockData && Array.isArray(view3d.blockData.parts) && view3d.blockData.parts.length > 0)
                              ? view3d.blockData.parts
                              : [{ shape: "cube", position: [0, 0, 0], scale: [1, 1, 1], color_role: "accent" }];

                for (let i = 0; i < parts.length; i++) {
                    const part = parts[i];
                    const pos = part.position || [0, 0, 0];
                    const sc = part.scale || [1, 1, 1];
                    const ox = Number(pos[0] || 0), oy = Number(pos[1] || 0), oz = Number(pos[2] || 0);
                    const sx = 0.55 * Number(sc[0] || 1), sy = 0.55 * Number(sc[1] || 1), sz = 0.55 * Number(sc[2] || 1);
                    const role = String(part.color_role || "accent");
                    const col = role === "good" ? Tokens.green
                              : (role === "warn" ? Tokens.yellow
                              : (role === "critical" ? Tokens.red
                              : (role === "info" ? Tokens.teal : Tokens.mauve)));
                    ctx.strokeStyle = col;
                    ctx.lineWidth = 1.8;

                    const shape = String(part.shape || "cube");
                    if (shape === "axes") {
                        const o = projectPt(ox, oy, oz, cx, cy, scalePx, cyaw, syaw, cpitch, spitch);
                        const axX = projectPt(ox + sx * 1.6, oy, oz, cx, cy, scalePx, cyaw, syaw, cpitch, spitch);
                        const axY = projectPt(ox, oy + sy * 1.6, oz, cx, cy, scalePx, cyaw, syaw, cpitch, spitch);
                        const axZ = projectPt(ox, oy, oz + sz * 1.6, cx, cy, scalePx, cyaw, syaw, cpitch, spitch);
                        ctx.strokeStyle = Tokens.red; ctx.beginPath(); ctx.moveTo(o.x, o.y); ctx.lineTo(axX.x, axX.y); ctx.stroke();
                        ctx.strokeStyle = Tokens.green; ctx.beginPath(); ctx.moveTo(o.x, o.y); ctx.lineTo(axY.x, axY.y); ctx.stroke();
                        ctx.strokeStyle = Tokens.blue; ctx.beginPath(); ctx.moveTo(o.x, o.y); ctx.lineTo(axZ.x, axZ.y); ctx.stroke();
                    } else if (shape === "sphere") {
                        for (let ring = 0; ring < 3; ring++) {
                            ctx.beginPath();
                            for (let s = 0; s <= 24; s++) {
                                const a = (s / 24.0) * Math.PI * 2;
                                const px = ring === 0 ? Math.cos(a) * sx : (ring === 1 ? Math.cos(a) * sx : 0);
                                const py = ring === 0 ? Math.sin(a) * sy : (ring === 2 ? Math.sin(a) * sy : 0);
                                const pz = ring === 1 ? Math.sin(a) * sz : (ring === 2 ? Math.cos(a) * sz : 0);
                                const pt = projectPt(ox + px, oy + py, oz + pz, cx, cy, scalePx, cyaw, syaw, cpitch, spitch);
                                if (s === 0) ctx.moveTo(pt.x, pt.y); else ctx.lineTo(pt.x, pt.y);
                            }
                            ctx.stroke();
                        }
                    } else if (shape === "cone") {
                        const apex = projectPt(ox, oy + sy, oz, cx, cy, scalePx, cyaw, syaw, cpitch, spitch);
                        ctx.beginPath();
                        for (let s = 0; s <= 16; s++) {
                            const a = (s / 16.0) * Math.PI * 2;
                            const pt = projectPt(ox + Math.cos(a) * sx, oy - sy, oz + Math.sin(a) * sz, cx, cy, scalePx, cyaw, syaw, cpitch, spitch);
                            if (s === 0) ctx.moveTo(pt.x, pt.y); else ctx.lineTo(pt.x, pt.y);
                            if (s % 4 === 0) {
                                ctx.moveTo(apex.x, apex.y); ctx.lineTo(pt.x, pt.y);
                                ctx.moveTo(pt.x, pt.y);
                            }
                        }
                        ctx.stroke();
                    } else {
                        // Box / cube wireframe with translucent front face
                        const verts = [
                            [-1, -1, -1], [1, -1, -1], [1, 1, -1], [-1, 1, -1],
                            [-1, -1,  1], [1, -1,  1], [1, 1,  1], [-1, 1,  1]
                        ].map(function(v) {
                            return projectPt(ox + v[0] * sx, oy + v[1] * sy, oz + v[2] * sz, cx, cy, scalePx, cyaw, syaw, cpitch, spitch);
                        });
                        const edges = [[0,1],[1,2],[2,3],[3,0],[4,5],[5,6],[6,7],[7,4],[0,4],[1,5],[2,6],[3,7]];
                        ctx.fillStyle = Qt.rgba(col.r, col.g, col.b, 0.10);
                        ctx.beginPath();
                        ctx.moveTo(verts[4].x, verts[4].y);
                        ctx.lineTo(verts[5].x, verts[5].y);
                        ctx.lineTo(verts[6].x, verts[6].y);
                        ctx.lineTo(verts[7].x, verts[7].y);
                        ctx.closePath();
                        ctx.fill();
                        for (let e = 0; e < edges.length; e++) {
                            const a = verts[edges[e][0]], b = verts[edges[e][1]];
                            ctx.beginPath(); ctx.moveTo(a.x, a.y); ctx.lineTo(b.x, b.y); ctx.stroke();
                        }
                    }
                }
            }
        }

        Text {
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: 6
            text: "Drag to orbit"
            font.family: Tokens.fontMono
            font.pixelSize: 9
            color: Tokens.subtext0
        }

        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.OpenHandCursor
            onPressed: function(mouse) {
                view3d._dragStartX = mouse.x;
                view3d._dragStartY = mouse.y;
            }
            onPositionChanged: function(mouse) {
                if (!(mouse.buttons & Qt.LeftButton)) return;
                const dx = mouse.x - view3d._dragStartX;
                const dy = mouse.y - view3d._dragStartY;
                view3d._dragStartX = mouse.x;
                view3d._dragStartY = mouse.y;
                view3d.yawDeg = ((view3d.yawDeg + dx * 0.65 + 180) % 360) - 180;
                view3d.pitchDeg = Math.max(-85, Math.min(85, view3d.pitchDeg + dy * 0.55));
            }
        }
    }
}
