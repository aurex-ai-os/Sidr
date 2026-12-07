pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "../../themes"

// Renders structured LaTeX math glyph/fraction/radical primitives from math_layout.py
ColumnLayout {
    id: mathRoot
    property var blockData: ({})
    spacing: 6

    Rectangle {
        Layout.fillWidth: true
        Layout.preferredHeight: 88
        radius: 8
        color: Tokens.glassRecessed
        border.color: Tokens.rimSubtle
        border.width: 1

        Canvas {
            id: mathCanvas
            anchors.fill: parent
            anchors.margins: 8
            onPaint: {
                const ctx = getContext("2d");
                ctx.clearRect(0, 0, width, height);
                const prims = (mathRoot.blockData && Array.isArray(mathRoot.blockData.primitives))
                              ? mathRoot.blockData.primitives
                              : [];
                if (prims.length === 0) return;

                ctx.strokeStyle = Tokens.mauve;
                ctx.fillStyle = Tokens.text;
                for (let i = 0; i < prims.length; i++) {
                    const p = prims[i];
                    const px = Number(p.x || 0) * width;
                    const py = Number(p.y || 0.5) * height;
                    if (p.kind === "line") {
                        ctx.strokeStyle = Tokens.text;
                        ctx.lineWidth = 1.6;
                        ctx.beginPath();
                        ctx.moveTo(px, py);
                        ctx.lineTo(Number(p.x2 || 0) * width, Number(p.y2 || 0.5) * height);
                        ctx.stroke();
                    } else if (p.kind === "radical") {
                        const topY = Number(p.y2 || 0.2) * height;
                        const endX = Number(p.x2 || 0.8) * width;
                        ctx.strokeStyle = Tokens.mauve;
                        ctx.lineWidth = 1.6;
                        ctx.beginPath();
                        ctx.moveTo(px, py);
                        ctx.lineTo(px + 6, py + 8);
                        ctx.lineTo(px + 12, topY);
                        ctx.lineTo(endX, topY);
                        ctx.stroke();
                    } else {
                        const fpx = Math.max(11, Math.round(18 * Number(p.size || 1.0)));
                        ctx.font = (p.italic ? "italic " : "") + fpx + "px \"" + Tokens.fontSans + "\", serif";
                        ctx.fillStyle = Tokens.text;
                        ctx.fillText(String(p.text || ""), px, py);
                    }
                }
            }
        }
    }

    Repeater {
        model: (mathRoot.blockData && Array.isArray(mathRoot.blockData.steps)) ? mathRoot.blockData.steps : []
        delegate: Text {
            required property string modelData
            required property int index
            Layout.fillWidth: true
            text: (index + 1) + ". " + modelData
            font.family: Tokens.fontSans
            font.pixelSize: 11
            color: Tokens.subtext1
            wrapMode: Text.WordWrap
        }
    }
}
