pragma ComponentBehavior: Bound
import QtQuick
import "../../themes"

// Renders equirectangular world map rings + highlighted regions & pins in Sidr Tokens palette
Rectangle {
    id: mapRoot
    property var blockData: ({})

    implicitHeight: 185
    radius: 8
    color: Tokens.glassRecessed
    border.color: Tokens.rimSubtle
    border.width: 1

    onBlockDataChanged: mapCanvas.requestPaint()

    Canvas {
        id: mapCanvas
        anchors.fill: parent
        anchors.margins: 6

        onPaint: {
            const ctx = getContext("2d");
            ctx.clearRect(0, 0, width, height);
            const layers = (mapRoot.blockData && Array.isArray(mapRoot.blockData.layers)) ? mapRoot.blockData.layers : [];
            const pins = (mapRoot.blockData && Array.isArray(mapRoot.blockData.pins)) ? mapRoot.blockData.pins : [];

            for (let i = 0; i < layers.length; i++) {
                const lyr = layers[i];
                const pts = lyr.points || [];
                if (pts.length < 3) continue;
                ctx.beginPath();
                for (let k = 0; k < pts.length; k++) {
                    const px = Number(pts[k][0] || 0) * width;
                    const py = Number(pts[k][1] || 0) * height;
                    if (k === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py);
                }
                ctx.closePath();
                ctx.fillStyle = lyr.highlighted
                    ? Qt.rgba(Tokens.mauve.r, Tokens.mauve.g, Tokens.mauve.b, 0.34)
                    : Qt.rgba(Tokens.surface1.r, Tokens.surface1.g, Tokens.surface1.b, 0.72);
                ctx.strokeStyle = lyr.highlighted ? Tokens.mauve : Tokens.overlay0;
                ctx.lineWidth = lyr.highlighted ? 1.5 : 1.0;
                ctx.fill();
                ctx.stroke();
            }

            for (let i = 0; i < pins.length; i++) {
                const p = pins[i];
                const px = Number(p.nx || 0.5) * width;
                const py = Number(p.ny || 0.5) * height;
                ctx.fillStyle = Tokens.green;
                ctx.strokeStyle = Tokens.crust;
                ctx.lineWidth = 1.5;
                ctx.beginPath();
                ctx.arc(px, py, 4.5, 0, Math.PI * 2);
                ctx.fill();
                ctx.stroke();

                ctx.fillStyle = Tokens.text;
                ctx.font = "10px \"" + Tokens.fontSans + "\"";
                ctx.fillText(String(p.label || ""), Math.min(width - 60, px + 7), Math.max(10, py + 3));
            }
        }
    }
}
