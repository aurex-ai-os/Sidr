pragma ComponentBehavior: Bound
import QtQuick
import "../../themes"

// Renders normalized 2D geometry constructions (polygons, triangles, circles, segments, points)
Rectangle {
    id: geoRoot
    property var blockData: ({})

    implicitHeight: 180
    radius: 8
    color: Tokens.glassRecessed
    border.color: Tokens.rimSubtle
    border.width: 1

    onBlockDataChanged: geoCanvas.requestPaint()

    Canvas {
        id: geoCanvas
        anchors.fill: parent
        anchors.margins: 8

        onPaint: {
            const ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);
            const prims = (geoRoot.blockData && Array.isArray(geoRoot.blockData.primitives))
                          ? geoRoot.blockData.primitives
                          : [];

            for (let i = 0; i < prims.length; i++) {
                const p = prims[i];
                const coords = p.coords || [];
                const role = String(p.color_role || "accent");
                const col = role === "good" ? Tokens.green
                          : (role === "warn" ? Tokens.yellow
                          : (role === "critical" ? Tokens.red
                          : (role === "info" ? Tokens.teal : Tokens.mauve)));
                ctx.strokeStyle = col;
                ctx.fillStyle = Qt.rgba(col.r, col.g, col.b, 0.14);
                ctx.lineWidth = 1.8;

                if (p.kind === "circle" && coords.length >= 3) {
                    const cx = coords[0] * width, cy = coords[1] * height;
                    const r = coords[2] * Math.min(width, height);
                    ctx.beginPath();
                    ctx.arc(cx, cy, Math.max(4, r), 0, Math.PI * 2);
                    ctx.fill();
                    ctx.stroke();
                    if (p.label) {
                        ctx.fillStyle = Tokens.text;
                        ctx.font = "10px \"" + Tokens.fontSans + "\"";
                        ctx.fillText(String(p.label), cx + 6, cy - 6);
                    }
                } else if (p.kind === "point" && coords.length >= 2) {
                    const px = coords[0] * width, py = coords[1] * height;
                    ctx.fillStyle = col;
                    ctx.beginPath();
                    ctx.arc(px, py, 4, 0, Math.PI * 2);
                    ctx.fill();
                    if (p.label) {
                        ctx.fillStyle = Tokens.text;
                        ctx.font = "10px \"" + Tokens.fontSans + "\"";
                        ctx.fillText(String(p.label), px + 6, py - 4);
                    }
                } else if (coords.length >= 4) {
                    ctx.beginPath();
                    ctx.moveTo(coords[0] * width, coords[1] * height);
                    for (let k = 2; k + 1 < coords.length; k += 2) {
                        ctx.lineTo(coords[k] * width, coords[k + 1] * height);
                    }
                    if (p.kind === "polygon") {
                        ctx.closePath();
                        ctx.fill();
                    }
                    ctx.stroke();
                    if (p.label) {
                        ctx.fillStyle = Tokens.text;
                        ctx.font = "10px \"" + Tokens.fontSans + "\"";
                        ctx.fillText(String(p.label), coords[0] * width + 4, coords[1] * height - 6);
                    }
                }
            }
        }
    }
}
